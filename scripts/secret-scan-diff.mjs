#!/usr/bin/env node
/**
 * Scan de segredo no diff staged (linhas ADICIONADAS apenas).
 *
 *   node scripts/secret-scan-diff.mjs
 *   node scripts/secret-scan-diff.mjs --paths=a.swift,b.swift
 *   node scripts/secret-scan-diff.mjs --diff=<texto>
 */
import fs from "node:fs";
import path from "node:path";
import { createHash } from "node:crypto";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const REPO_ROOT = process.env.HEXA_GATE_ROOT
  ? path.resolve(process.env.HEXA_GATE_ROOT)
  : path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");

export const ALLOWLIST_PATH = path.join(REPO_ROOT, ".githooks", "secret-scan-allowlist.json");

export const SECRET_PATTERNS = [
  { rule: "pem-private-key", re: /-----BEGIN[A-Z ]*PRIVATE KEY-----[ \t]*(?:[A-Za-z0-9+/=]+[ \t]*)?(?:\r?\n[ \t]*(?:[A-Za-z0-9+/=]+[ \t]*|[A-Za-z-]+: [^\r\n]*)?)*-----END[A-Z ]*PRIVATE KEY-----/g },
  { rule: "aws-access-key", re: /\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/g },
  { rule: "github-fine-grained-pat", re: /\bgithub_pat_[A-Za-z0-9_]{22,}\b/g },
  { rule: "openai-key", re: /(?<![A-Za-z0-9-])sk-[A-Za-z0-9_-]{20,}\b/g },
  { rule: "github-pat", re: /\bgh[pousr]_[A-Za-z0-9_]{20,}\b/g },
  { rule: "slack-token", re: /\bxox[baprs]-[A-Za-z0-9-]{10,}\b/g },
  { rule: "pem-private-key", re: /-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----/g },
  { rule: "bearer-token", re: /\bBearer\s+[A-Za-z0-9\-._~+/]{12,}=*\b/g },
  {
    rule: "generic-api-key-assignment",
    re: /(?:api[_-]?key|secret[_-]?key|access[_-]?token)\s*[:=]\s*['"]?[A-Za-z0-9_\-]{20,}['"]?/gi,
  },
  { rule: "jwt-token", re: /\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{5,}\b/g },
  { rule: "google-api-key", re: /\bAIza[0-9A-Za-z_-]{35}\b/g },
];

const KEY_MARKERS = [{ rule: "private-key-marker", re: /-----BEGIN [A-Z0-9 ]*KEY-----/g }];

const AMBIENT_CREDENTIAL_HEADER_RE = /(?:authorization|x-api-key|x-auth-token|cookie|set-cookie|proxy-authorization)[ \t]*:[ \t]*(.{1,120})/gi;
const AMBIENT_PLACEHOLDER_RE = /^[<$({]|^your_/i;

function scanAmbientCredential(content) {
  AMBIENT_CREDENTIAL_HEADER_RE.lastIndex = 0;
  let match;
  const hits = [];
  while ((match = AMBIENT_CREDENTIAL_HEADER_RE.exec(content)) !== null) {
    const value = match[1].trim();
    if (value.length < 8) continue;
    const stripped = value.replace(/^Bearer\s+/i, "");
    if (AMBIENT_PLACEHOLDER_RE.test(stripped)) continue;
    hits.push(value);
  }
  return hits;
}

export function valueHash(value) {
  return createHash("sha256").update(value).digest("hex");
}

export function loadAllowlist(allowlistPath = ALLOWLIST_PATH) {
  if (!fs.existsSync(allowlistPath)) return [];
  let parsed;
  try {
    parsed = JSON.parse(fs.readFileSync(allowlistPath, "utf8"));
  } catch {
    throw new Error(`allowlist de segredo inválida (${allowlistPath}): JSON quebrado`);
  }
  if (!Array.isArray(parsed)) {
    throw new Error(`allowlist de segredo inválida (${allowlistPath}): esperado array de {path, valueHash, motivo}`);
  }
  for (const entry of parsed) {
    if (typeof entry.path !== "string" || !entry.path
      || typeof entry.valueHash !== "string" || !/^[0-9a-f]{64}$/.test(entry.valueHash)
      || typeof entry.motivo !== "string" || entry.motivo.trim().length === 0) {
      throw new Error(
        `allowlist de segredo inválida (${allowlistPath}): entrada sem path exato, valueHash sha256 ou motivo preenchido: ${JSON.stringify(entry)}`,
      );
    }
  }
  return parsed;
}

function allowedBy(allowlist, file, value) {
  const hash = valueHash(value);
  return allowlist.some((entry) => entry.path === file && entry.valueHash === hash);
}

function decodeGitQuotedPath(quoted) {
  const bytes = [];
  for (let i = 0; i < quoted.length; i++) {
    const ch = quoted[i];
    if (ch === "\\") {
      const next = quoted[i + 1];
      if (next === '"' || next === "\\") {
        bytes.push(next.charCodeAt(0));
        i += 1;
        continue;
      }
      const octal = quoted.slice(i + 1, i + 4);
      if (/^[0-3][0-7]{2}$/.test(octal)) {
        bytes.push(Number.parseInt(octal, 8));
        i += 3;
        continue;
      }
    }
    bytes.push(...Buffer.from(ch, "utf8"));
  }
  const decoded = Buffer.from(bytes).toString("utf8");
  return Buffer.from(decoded, "utf8").equals(Buffer.from(bytes))
    ? decoded
    : quoted.replace(/\\([\\"])/g, "$1");
}

export function scanDiff(diffText, { allowlist = [], patterns = null } = {}) {
  const allPatterns = [...(patterns ?? SECRET_PATTERNS), ...KEY_MARKERS];
  const violations = [];
  const seen = new Set();
  let currentFile = null;
  let newLine = 0;
  for (const rawLine of diffText.split("\n")) {
    const fileMatch = rawLine.match(/^\+\+\+ (.*?)(?:\t+)?$/);
    if (fileMatch) {
      let raw = fileMatch[1];
      if (raw.startsWith('"') && raw.endsWith('"') && raw.length >= 3) {
        raw = decodeGitQuotedPath(raw.slice(1, -1));
      }
      currentFile = raw.replace(/^b\//, "");
      continue;
    }
    const hunk = rawLine.match(/^@@ -\d+(?:,\d+)? \+(\d+)/);
    if (hunk) {
      newLine = Number.parseInt(hunk[1], 10);
      continue;
    }
    if (currentFile === null) continue;
    if (!rawLine.startsWith("+")) {
      if (!rawLine.startsWith("-") && !rawLine.startsWith("\\")) newLine += 1;
      continue;
    }
    const content = rawLine.slice(1);
    const line = newLine;
    newLine += 1;
    for (const value of scanAmbientCredential(content)) {
      const hash = valueHash(value);
      const key = `${currentFile}:${line}:${hash}`;
      if (seen.has(key)) continue;
      if (allowedBy(allowlist, currentFile, value)) continue;
      seen.add(key);
      violations.push({ file: currentFile, line, rule: "ambient-credential-header", valueHash: hash });
    }
    for (const pattern of allPatterns) {
      pattern.re.lastIndex = 0;
      let match;
      while ((match = pattern.re.exec(content)) !== null) {
        const value = match[0];
        const hash = valueHash(value);
        const key = `${currentFile}:${line}:${hash}`;
        if (seen.has(key)) continue;
        if (allowedBy(allowlist, currentFile, value)) continue;
        seen.add(key);
        violations.push({
          file: currentFile,
          line,
          rule: pattern.rule,
          valueHash: hash,
        });
      }
    }
  }
  return violations;
}

function stagedDiff(paths) {
  const args = ["diff", "--cached", "--unified=0", "--no-ext-diff", "--no-color"];
  if (paths && paths.length > 0) args.push("--", ...paths);
  const gitBin = fs.existsSync("/opt/homebrew/bin/git") ? "/opt/homebrew/bin/git" : "git";
  const env = { ...process.env, PATH: `/opt/homebrew/bin:/usr/local/bin:${process.env.PATH || ""}` };
  const proc = spawnSync(gitBin, args, { cwd: REPO_ROOT, encoding: "utf8", env, maxBuffer: 64 * 1024 * 1024 });
  if (proc.status !== 0) {
    console.error(`[secret-scan] git diff falhou: ${proc.stderr || proc.error?.message || "erro desconhecido"}`);
    process.exit(proc.status ?? 1);
  }
  return proc.stdout;
}

function parseArgs(argv) {
  const args = { paths: null, diff: null };
  for (const raw of argv) {
    if (raw.startsWith("--paths=")) {
      args.paths = raw.slice("--paths=".length).split(",").map((p) => p.trim()).filter(Boolean);
    } else if (raw.startsWith("--diff=")) {
      args.diff = raw.slice("--diff=".length);
    } else {
      console.error(`[secret-scan] argumento desconhecido: ${raw}`);
      process.exit(2);
    }
  }
  return args;
}

function main(argv = process.argv.slice(2)) {
  const { paths, diff } = parseArgs(argv);
  const allowlist = loadAllowlist();
  const diffText = diff !== null ? diff : stagedDiff(paths);
  const violations = scanDiff(diffText, { allowlist });
  if (violations.length === 0) {
    console.log(`[secret-scan] OK: nenhum segredo nas linhas adicionadas do diff (allowlist: ${allowlist.length} entrada(s)).`);
    return 0;
  }
  console.error(`\n[secret-scan] REPROVADO: ${violations.length} possível(is) segredo(s) no diff staged:`);
  for (const violation of violations) {
    console.error(`  [${violation.rule}] ${violation.file}:${violation.line} (sha256 do valor: ${violation.valueHash.slice(0, 12)}…)`);
  }
  console.error("\n  Remova o segredo ou justifique em .githooks/secret-scan-allowlist.json com {path, valueHash, motivo}.");
  return 1;
}

const isDirectRun = process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isDirectRun) process.exitCode = main();