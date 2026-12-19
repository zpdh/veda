#!/usr/bin/env node
// Minimal GitHub REST helper that reuses the stored git credential (GCM) without printing it.
// Usage: node scripts/gh.mjs <METHOD> <PATH> [JSON_BODY | @file]
// PATH may omit the leading slash (preferred on Git Bash): "repos/zpdh/veda-backend/pulls"
// Example: node scripts/gh.mjs POST repos/zpdh/veda-backend/pulls '{"title":"x","head":"feat/x","base":"dev"}'
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";

function normalizePath(p) {
  // Git Bash (MSYS) rewrites "/repos/..." to "C:/Program Files/Git/repos/...".
  const m = p.match(/^[A-Za-z]:.*?\/Git(\/.*)$/);
  if (m) p = m[1];
  return p.startsWith("/") ? p : `/${p}`;
}

function getToken() {
  if (process.env.GITHUB_TOKEN) return process.env.GITHUB_TOKEN;
  const out = execFileSync("git", ["credential", "fill"], {
    input: "protocol=https\nhost=github.com\n\n",
    encoding: "utf8",
  });
  const line = out.split(/\r?\n/).find((l) => l.startsWith("password="));
  if (!line) throw new Error("No GitHub credential found");
  return line.slice("password=".length);
}

const [method, rawPath, rawBody] = process.argv.slice(2);
if (!method || !rawPath) {
  console.error("Usage: node scripts/gh.mjs <METHOD> <PATH> [JSON_BODY | @file]");
  process.exit(2);
}
const path = normalizePath(rawPath);

let body;
if (rawBody) {
  const text = rawBody.startsWith("@") ? readFileSync(rawBody.slice(1), "utf8") : rawBody;
  body = JSON.stringify(JSON.parse(text));
}

const res = await fetch(`https://api.github.com${path}`, {
  method: method.toUpperCase(),
  headers: {
    Authorization: `Bearer ${getToken()}`,
    Accept: "application/vnd.github+json",
    "X-GitHub-Api-Version": "2022-11-28",
    "User-Agent": "veda-worker",
    ...(body ? { "Content-Type": "application/json" } : {}),
  },
  body,
});
const text = await res.text();
let data;
try { data = JSON.parse(text); } catch { data = text; }
if (!res.ok) {
  console.error(`GitHub API ${res.status}: ${typeof data === "string" ? data : JSON.stringify(data)}`);
  process.exit(1);
}
const summary = data && typeof data === "object"
  ? {
      number: data.number,
      html_url: data.html_url,
      state: data.state,
      merged: data.merged,
      login: data.user?.login,
      title: data.title,
      message: data.message,
    }
  : data;
console.log(JSON.stringify(summary, null, 2));
