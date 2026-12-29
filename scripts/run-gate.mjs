#!/usr/bin/env node
/**
 * Executa os estágios de gate de um chamador. Lista em `scripts/gate-manifest.json`.
 *
 *   node scripts/run-gate.mjs --caller=pre-commit [--paths=a.swift,b.swift]
 *   node scripts/run-gate.mjs --caller=pre-push --from=<local_sha> --base=<remote_sha>
 */
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const MANIFEST_PATH = path.join(REPO_ROOT, "scripts", "gate-manifest.json");
const MANIFEST_SCHEMA = "hexa-gate-manifest/1";
const FLAG_TOKENS = ["paths", "from", "base"];
const TOKEN_PATTERN = /\{\{(\w+)\}\}/g;

class GateManifestError extends Error {}

function parseArgs(argv = process.argv.slice(2)) {
  const flags = {};
  for (const raw of argv) {
    const match = /^--([a-z]+)=(.*)$/.exec(raw);
    if (!match) throw new GateManifestError(`argumento não reconhecido: ${raw}`);
    const [, name, value] = match;
    if (name !== "caller" && !FLAG_TOKENS.includes(name)) {
      throw new GateManifestError(`flag não reconhecida: --${name}`);
    }
    flags[name] = value;
  }
  return flags;
}

function assertStage(caller, stage, index, seenNames) {
  if (!stage || typeof stage !== "object") {
    throw new GateManifestError(`caller ${caller}: estágio ${index} não é objeto`);
  }
  const name = typeof stage.name === "string" ? stage.name.trim() : "";
  const command = typeof stage.command === "string" ? stage.command.trim() : "";
  if (!name) throw new GateManifestError(`caller ${caller}: estágio ${index} sem nome`);
  if (!command) throw new GateManifestError(`caller ${caller}: estágio ${name} sem comando`);
  if (seenNames.has(name)) throw new GateManifestError(`caller ${caller}: estágio duplicado ${name}`);
  seenNames.add(name);
  for (const [, token] of command.matchAll(TOKEN_PATTERN)) {
    if (!FLAG_TOKENS.includes(token)) {
      throw new GateManifestError(`caller ${caller}: estágio ${name} com token desconhecido {{${token}}}`);
    }
  }
}

function loadManifest() {
  if (!fs.existsSync(MANIFEST_PATH)) {
    throw new GateManifestError(`manifesto ausente: ${path.relative(REPO_ROOT, MANIFEST_PATH)}`);
  }
  let manifest;
  try {
    manifest = JSON.parse(fs.readFileSync(MANIFEST_PATH, "utf-8"));
  } catch (err) {
    throw new GateManifestError(`manifesto ilegível: ${err instanceof Error ? err.message : String(err)}`);
  }
  if (!manifest || typeof manifest !== "object" || manifest.schema !== MANIFEST_SCHEMA) {
    throw new GateManifestError(`manifesto com schema inválido (esperado ${MANIFEST_SCHEMA})`);
  }
  const callers = manifest.callers;
  if (!callers || typeof callers !== "object" || Array.isArray(callers)) {
    throw new GateManifestError("manifesto sem mapa de callers");
  }
  for (const [caller, definition] of Object.entries(callers)) {
    const stages = definition && definition.stages;
    if (!Array.isArray(stages) || stages.length === 0) {
      throw new GateManifestError(`caller ${caller}: sem estágios`);
    }
    const seenNames = new Set();
    stages.forEach((stage, index) => assertStage(caller, stage, index, seenNames));
  }
  return callers;
}

function resolveCommand(command, flags) {
  const resolved = command
    .replace(TOKEN_PATTERN, (_match, token) => {
      const value = flags[token];
      return value ? `--${token}=${value}` : "";
    })
    .replace(/\s+/g, " ")
    .trim();
  return resolved.split(" ").filter(Boolean);
}

function stageEnv(flags) {
  return {
    ...process.env,
    HEXA_GATE_PATHS: flags.paths ?? process.env.HEXA_GATE_PATHS ?? "",
  };
}

function runStage(caller, stage, flags) {
  const argv = resolveCommand(stage.command, flags);
  console.log(`[run-gate] caller=${caller} stage=${stage.name}`);
  const result = spawnSync(argv[0], argv.slice(1), {
    cwd: REPO_ROOT,
    stdio: "inherit",
    env: stageEnv(flags),
  });
  if (result.error) {
    console.error(`[run-gate] caller=${caller} stage=${stage.name} falhou ao iniciar: ${result.error.message}`);
    return 1;
  }
  return typeof result.status === "number" ? result.status : 1;
}

export function main(argv = process.argv.slice(2)) {
  let flags;
  try {
    flags = parseArgs(argv);
  } catch (err) {
    console.error(`[run-gate] ${err.message}`);
    return 2;
  }
  if (!flags.caller) {
    console.error("[run-gate] --caller=<id> é obrigatório");
    return 2;
  }

  let callers;
  try {
    callers = loadManifest();
  } catch (err) {
    if (err instanceof GateManifestError) {
      console.error(`[run-gate] ${err.message}`);
      return 2;
    }
    throw err;
  }

  const caller = flags.caller;
  const definition = callers[caller];
  if (!definition) {
    console.error(`[run-gate] caller desconhecido: ${caller} (manifesto: ${Object.keys(callers).join(", ")})`);
    return 2;
  }

  for (const stage of definition.stages) {
    const status = runStage(caller, stage, flags);
    if (status !== 0) {
      console.error(`[run-gate] caller=${caller} stage=${stage.name} reprovou com exit ${status}`);
      return status;
    }
  }

  console.log(`[run-gate] caller=${caller} OK (${definition.stages.length} estágios)`);
  return 0;
}

const isDirectRun = Boolean(process.argv[1])
  && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url));
if (isDirectRun) {
  process.exitCode = main();
}