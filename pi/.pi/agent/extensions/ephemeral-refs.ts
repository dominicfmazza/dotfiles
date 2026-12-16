// Blocks plan labels such as "Phase 2" or "M1" in titles and answers.
// The README in pi/.pi/agent describes the checks and the settings.

import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";

type Mode = "block" | "warn" | "off";

const FEEDBACK_TYPE = "ephemeral-refs";

// "Phase 2", "Option B", "Fix 3a", or a code such as "M1" or "D22".
// The lookahead skips a version such as "Section 5.2".
const LABEL_SRC = String.raw`(?:[A-Z][a-z]{2,} (?:\d{1,2}[a-z]?|[A-H])|[A-Z]{1,2}\d{1,2}[a-z]?)(?![\w]|\.\d)`;

const LABEL_RANGE_SRC = String.raw`${LABEL_SRC}(?:\s*(?:-|–|to)\s*${LABEL_SRC})?`;

// A Conventional Commit prefix, for example "feat(PROJ-1)!: ".
const CC_PREFIX_SRC = String.raw`(?:[a-z]+(?:\([^)]*\))?!?:\s*)?`;

const LEAD_RE = new RegExp(String.raw`^\s*${CC_PREFIX_SRC}(${LABEL_RANGE_SRC})\s*(?::|\.\s|—|–|-\s|\s*$)`);

const LINE_LEAD_RE = new RegExp(
	String.raw`^\s*(?:[-*+]|\d+[.)])?\s*\**(${LABEL_RANGE_SRC})\**\s*(?::|—|–|-\s)`,
	"gm",
);

// An answer defines a label in a heading, a bold lead, a lead, or a table key.
const DEF_RES = [
	new RegExp(String.raw`^\s*#{1,6}\s*(?:\d+\.\s*)?(${LABEL_SRC})`, "gm"),
	new RegExp(String.raw`^\s*(?:[-*+]|\d+[.)])?\s*\*\*(${LABEL_SRC})`, "gm"),
	new RegExp(String.raw`^\s*(?:[-*+]|\d+[.)])?\s*(${LABEL_SRC})\s*(?::|—|–|-\s)`, "gm"),
	new RegExp(String.raw`^\s*\|\s*\**(${LABEL_SRC})\**\s*\|`, "gm"),
];

function resolveMode(raw: string | undefined): Mode {
	const v = (raw ?? "").trim().toLowerCase();
	if (v === "off" || v === "warn") return v;
	return "block";
}

function allowlist(): Set<string> {
	return new Set(
		(process.env.PI_EPHEMERAL_REFS_ALLOW ?? "")
			.split(",")
			.map((s) => s.trim())
			.filter(Boolean),
	);
}

// A label in code, a URL, or a quote is a mention, not a reference.
export function clean(text: string): string {
	return text
		.replace(/```[\s\S]*?```/g, " ")
		.replace(/`[^`\n]*`/g, " ")
		.replace(/https?:\/\/\S+/g, " ")
		.replace(/^\s*>.*$/gm, " ")
		.replace(/"[^"\n]{1,80}"/g, " ")
		.replace(/“[^”\n]{1,80}”/g, " ");
}

export function definedLabels(text: string): Set<string> {
	const out = new Set<string>();
	const t = clean(text);
	for (const re of DEF_RES) {
		re.lastIndex = 0;
		for (const m of t.matchAll(re)) out.add(m[1]);
	}
	return out;
}

function escapeRe(s: string): string {
	return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

// The first letter matches both cases: "Phase 2" also finds "phase 2".
function labelRe(label: string): RegExp {
	const first = label[0];
	const head = /[A-Za-z]/.test(first) ? `[${first.toUpperCase()}${first.toLowerCase()}]` : escapeRe(first);
	return new RegExp(String.raw`(?<![\w-])${head}${escapeRe(label.slice(1))}(?![\w]|\.\d)`);
}

export function usedLabels(text: string, known: Iterable<string>, allow: Set<string>): string[] {
	const t = clean(text);
	const out: string[] = [];
	for (const lab of known) {
		if (allow.has(lab)) continue;
		if (labelRe(lab).test(t)) out.push(lab);
	}
	return out;
}

export function leadLabel(title: string, allow: Set<string>): string | undefined {
	const m = LEAD_RE.exec(title.split("\n")[0] ?? "");
	if (!m || allow.has(m[1])) return undefined;
	return m[1];
}

export function lineLeadLabels(body: string, allow: Set<string>): string[] {
	const out = new Set<string>();
	LINE_LEAD_RE.lastIndex = 0;
	for (const m of clean(body).matchAll(LINE_LEAD_RE)) if (!allow.has(m[1])) out.add(m[1]);
	return [...out];
}

export function answerText(content: unknown): string {
	if (typeof content === "string") return content;
	if (!Array.isArray(content)) return "";
	return (content as Array<Record<string, unknown>>)
		.filter((p) => p && p.type === "text")
		.map((p) => String(p.text ?? ""))
		.join("\n");
}

export interface Artifact {
	kind: "task" | "commit" | "mr";
	title?: string;
	body?: string;
}

function shellString(src: string, flag: string): string[] {
	const re = new RegExp(String.raw`(?:^|\s)${flag}\s*(?:=\s*)?(?:"((?:[^"\\]|\\.)*)"|'([^']*)')`, "g");
	return [...src.matchAll(re)].map((m) => (m[1] ?? m[2] ?? "").replace(/\\(["\\$`])/g, "$1"));
}

function expandHome(p: string): string {
	return p.startsWith("~/") ? homedir() + p.slice(1) : p;
}

// Reads -m, --message, -F - with a heredoc, and -F with an absolute path.
export function commitMessages(command: string): string[] {
	const out: string[] = [];
	for (const seg of command.split(/&&|\|\||;|\n(?=\S)/)) {
		if (!/\bgit\s+(?:-C\s+\S+\s+)?commit\b/.test(seg)) continue;
		const ms = shellString(seg, "(?:-m|--message)");
		if (ms.length > 0) out.push(ms.join("\n\n"));
		const f = /\s(?:-F|--file)(?:\s+|=)(\S+)/.exec(seg);
		if (!f) continue;
		if (f[1] === "-") {
			const start = command.indexOf(seg);
			const doc = /<<-?\s*(['"]?)(\w+)\1[^\n]*\n([\s\S]*?)\n\s*\2\s*(?:\n|$)/.exec(command.slice(start));
			if (doc) out.push(doc[3]);
		} else {
			try {
				out.push(readFileSync(expandHome(f[1].replace(/^["']|["']$/g, "")), "utf8"));
			} catch {
				// A relative path needs the `cd` of the command. The check skips it.
			}
		}
	}
	return out;
}

export function artifactsOf(toolName: string, input: Record<string, unknown>): Artifact[] {
	const str = (v: unknown) => (typeof v === "string" ? v : undefined);
	const out: Artifact[] = [];
	if (toolName === "TaskCreate" || toolName === "TaskUpdate" || toolName === "todo") {
		const title = str(input.subject) ?? str(input.text);
		const body = str(input.description);
		if (title || body) out.push({ kind: "task", title, body });
	} else if (toolName === "bash") {
		const cmd = str(input.command) ?? "";
		for (const msg of commitMessages(cmd)) {
			const [subject, ...rest] = msg.split("\n");
			out.push({ kind: "commit", title: subject, body: rest.join("\n") });
		}
		if (/\bglab\s+mr\s+(?:create|update)\b/.test(cmd)) {
			const title = shellString(cmd, "(?:--title|-t)")[0];
			const body = shellString(cmd, "(?:--description|-d)")[0];
			if (title || body) out.push({ kind: "mr", title, body });
		}
	} else if (toolName === "codemode") {
		const code = str(input.code) ?? "";
		if (/gitlab/i.test(code)) {
			const lit = (key: string) =>
				[...code.matchAll(new RegExp(String.raw`\b${key}\s*:\s*(["'\`])((?:\\.|(?!\1)[\s\S])*)\1`, "g"))].map(
					(m) => m[2],
				);
			const titles = lit("title");
			const bodies = lit("description");
			if (titles.length || bodies.length) out.push({ kind: "mr", title: titles[0], body: bodies.join("\n") });
		}
	} else if (/gitlab/i.test(toolName)) {
		const title = str(input.title);
		const body = str(input.description);
		if (title || body) out.push({ kind: "mr", title, body });
	}
	return out;
}

export interface Turn {
	role: string;
	text: string;
}

function branchTurns(ctx: ExtensionContext): Turn[] {
	const out: Turn[] = [];
	for (const e of ctx.sessionManager.getBranch()) {
		if (e.type !== "message") continue;
		const m = e.message as { role: string; content: unknown };
		if (m.role === "assistant" || m.role === "user") out.push({ role: m.role, text: answerText(m.content) });
	}
	return out;
}

function sessionLabels(turns: Turn[]): Set<string> {
	const out = new Set<string>();
	for (const t of turns) if (t.role === "assistant") for (const l of definedLabels(t.text)) out.add(l);
	return out;
}

export interface AnswerHit {
	label: string;
	excerpt: string;
}

// A hit is a label from an earlier answer that an answer of this run uses.
// An answer that defines the label again gives it a name, so it is not a hit.
export function answerHits(turns: Turn[], allow: Set<string>): AnswerHit[] {
	let lastUser = -1;
	for (let i = turns.length - 1; i >= 0; i--) {
		if (turns[i].role === "user") {
			lastUser = i;
			break;
		}
	}
	const known = new Set<string>();
	const hits = new Map<string, AnswerHit>();
	turns.forEach((t, i) => {
		if (t.role !== "assistant") return;
		const own = definedLabels(t.text);
		if (i > lastUser) {
			const c = clean(t.text);
			for (const lab of usedLabels(t.text, known, allow)) {
				if (own.has(lab) || hits.has(lab)) continue;
				const at = c.search(labelRe(lab));
				const excerpt = c
					.slice(Math.max(0, at - 50), at + lab.length + 50)
					.replace(/\s+/g, " ")
					.trim();
				hits.set(lab, { label: lab, excerpt });
			}
		}
		for (const l of own) known.add(l);
	});
	return [...hits.values()];
}

function titleReason(kind: Artifact["kind"], title: string, label: string): string {
	const what = { task: "task subject", commit: "commit subject", mr: "MR title" }[kind];
	return [
		`Ephemeral reference: the ${what} starts with the label "${label}".`,
		`  ${title.split("\n")[0]}`,
		"",
		"A label has meaning only inside the plan. A reader cannot look it up.",
		"Remove the label. Name the work by what it does.",
		"Use a ticket ID for a link to other work.",
	].join("\n");
}

function bodyNote(labels: string[]): string {
	return [
		`Ephemeral reference: the text uses these labels: ${labels.join(", ")}.`,
		"A reader of the commit, MR, or task cannot resolve them.",
		"Amend the text. Name each thing by what it is, or use a ticket ID.",
	].join("\n");
}

function answerFeedback(hits: AnswerHit[]): string {
	return [
		"Ephemeral reference check of your last answer.",
		"These labels come from an earlier answer. A reader cannot resolve them:",
		...hits.slice(0, 8).map((h) => `- "${h.label}": …${h.excerpt}…`),
		"",
		"Write the answer again. Replace each label with the name of the thing.",
		"Keep the content the same. Do not mention this check.",
	].join("\n");
}

export default function ephemeralRefsExtension(pi: ExtensionAPI) {
	const notes = new Map<string, string>();
	// One rewrite for each user message, so a false hit cannot loop.
	let rewroteFor: string | undefined;

	pi.on("tool_call", async (event, ctx) => {
		const mode = resolveMode(process.env.PI_EPHEMERAL_REFS);
		if (mode === "off") return undefined;
		const arts = artifactsOf(event.toolName, event.input as Record<string, unknown>);
		if (arts.length === 0) return undefined;
		const allow = allowlist();

		for (const a of arts) {
			const lab = a.title ? leadLabel(a.title, allow) : undefined;
			if (!lab || !a.title) continue;
			if (mode === "warn") {
				if (ctx.hasUI) ctx.ui.notify(`Ephemeral reference in a ${a.kind} title: ${lab}`, "warning");
				continue;
			}
			return { block: true, reason: titleReason(a.kind, a.title, lab) };
		}

		const known = sessionLabels(branchTurns(ctx));
		const found = new Set<string>();
		for (const a of arts) {
			const text = [a.title ?? "", a.body ?? ""].join("\n");
			for (const l of usedLabels(text, known, allow)) found.add(l);
			if (a.body) for (const l of lineLeadLabels(a.body, allow)) found.add(l);
		}
		if (found.size > 0) {
			notes.set(event.toolCallId, bodyNote([...found]));
			if (ctx.hasUI) ctx.ui.notify(`Ephemeral reference in a ${arts[0].kind}: ${[...found].join(", ")}`, "warning");
		}
		return undefined;
	});

	pi.on("tool_result", async (event) => {
		const note = notes.get(event.toolCallId);
		if (!note) return undefined;
		notes.delete(event.toolCallId);
		return { content: [...event.content, { type: "text", text: `\n${note}` }] };
	});

	pi.on("agent_before_settle", async (event, ctx) => {
		const mode = resolveMode(process.env.PI_EPHEMERAL_REFS);
		if (mode === "off" || event.outcome !== "completed") return undefined;

		const branch = ctx.sessionManager.getBranch();
		let userId: string | undefined;
		for (let i = branch.length - 1; i >= 0 && !userId; i--) {
			const e = branch[i];
			if (e.type === "message" && (e.message as { role: string }).role === "user") userId = e.id;
		}
		if (!userId || rewroteFor === userId) return undefined;

		const hits = answerHits(branchTurns(ctx), allowlist());
		if (hits.length === 0) return undefined;
		const labels = hits.map((h) => h.label).join(", ");

		if (mode === "warn" || !event.context.canContinue) {
			if (ctx.hasUI) ctx.ui.notify(`Ephemeral reference in the answer: ${labels}`, "warning");
			return undefined;
		}

		rewroteFor = userId;
		if (ctx.hasUI) ctx.ui.notify(`Ephemeral reference in the answer: ${labels}. Asking for a rewrite.`, "warning");
		return {
			entries: [
				...event.entries,
				{ type: "custom_message", customType: FEEDBACK_TYPE, content: answerFeedback(hits), display: false },
			],
			continue: true,
		};
	});
}
