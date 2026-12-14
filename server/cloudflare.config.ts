/// <reference types="node" />
import { readFileSync } from 'node:fs'
import { fileURLToPath, URL as NodeURL } from 'node:url'
import { bindings, defineConfig } from 'cf/config'
import * as entrypoint from './src/index.ts' with { type: 'cf-worker' }

// Parses one "NAME=value" line without regex, step by step:
//   1. find the first "=" (a line without one, or starting with one, is skipped)
//   2. the name (text before "=", trimmed) must be non-empty and contain only
//      letters, digits and underscores — first character cannot be a digit
//   3. the value is everything after "=", trimmed; one matching pair of
//      surrounding quotes ("..." or '...') is stripped if present
function parseEnvLine(line: string): { name: string; value: string } | null {
  const eq = line.indexOf('=')
  if (eq <= 0) return null

  const name = line.slice(0, eq).trim()
  if (name.length === 0) return null
  for (let i = 0; i < name.length; i++) {
    const ch = name[i]
    const isLetter = (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z')
    const isDigit = ch >= '0' && ch <= '9'
    if (!isLetter && ch !== '_' && !(i > 0 && isDigit)) return null
  }

  let value = line.slice(eq + 1).trim()
  if (value.length >= 2) {
    const first = value[0]
    const last = value[value.length - 1]
    const quoted = (first === '"' && last === '"') || (first === "'" && last === "'")
    if (quoted) value = value.slice(1, -1)
  }

  return { name, value }
}

// Ownership values (domain, worker name, R2 bucket) live in .env — see
// .env.example. Real environment variables (shell/CI) override the file.
function loadEnvFile(): Record<string, string> {
  const out: Record<string, string> = {}
  let text: string
  try {
    // NodeURL, not the global URL: the program carries two conflicting global
    // URL declarations (node types vs generated worker types); this keeps them aligned.
    text = readFileSync(fileURLToPath(new NodeURL('./.env', import.meta.url)), 'utf8')
  } catch {
    return out // missing .env — env() below reports which values are absent
  }
  for (const rawLine of text.split('\n')) {
    // tolerate CRLF line endings
    const line = rawLine.endsWith('\r') ? rawLine.slice(0, -1) : rawLine
    const entry = parseEnvLine(line)
    if (entry) out[entry.name] = entry.value
  }
  return out
}

const fileEnv = loadEnvFile()

function env(name: string): string {
  const value = process.env[name] || fileEnv[name]
  if (!value) {
    throw new Error(`[zscripts] ${name} is not set — copy .env.example to .env and fill it in`)
  }
  return value
}

export default defineConfig({
  worker: {
    name: env('WORKER_NAME'),
    compatibilityDate: '2026-10-06',
    entrypoint,
    domains: [env('DOMAIN')],
    env: {
      BUCKET: bindings.r2({ name: env('R2_BUCKET_NAME') }),
      // API key required (X-API-Key header) for authenticated PUTs.
      // Local value: .dev.vars (symlink to .env); prod: cf workers secrets update.
      API_KEY: bindings.secret(),
    }
  }
})
