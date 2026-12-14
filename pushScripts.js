#!/usr/bin/env node
/**
 * pushScripts.js — compile the OS toolkits under scripts/ and upload them
 * to the zscripts server (local dev, staging, or prod).
 *
 * Usage:
 *   node pushScripts.js --target dev|staging|prod [options]
 *
 * Options:
 *   --target <dev|staging|prod>  Target server (required):
 *       dev      local dev server (DEV_URL, default http://localhost:5173)
 *       staging  staging server   (STAGING_URL, default https://staging.<DOMAIN>)
 *       prod     production       (PROD_URL,  default https://<DOMAIN>)
 *   --os <name>          Only process this OS dir under scripts/
 *   --dry-run            Compile + list what would be pushed, upload nothing
 *   --no-compile         Skip the compile step, push files as-is
 *   -h, --help           Show this help
 *
 * Behavior:
 *   1. For each selected OS dir, runs its compile script (compile.sh) when
 *      present, producing the distributable (cachyos -> zsc.sh). A dir with
 *      only compile.ps1 is warned about on non-Windows machines.
 *   2. Uploads every file under scripts/<os>/functions/ and
 *      scripts/<os>/profiles/ plus the compiled artifact scripts/<os>/zsc.*
 *      via PUT, keyed by repo-relative path
 *      (e.g. scripts/cachyos/zsc.sh), sending the X-API-Key header.
 *
 * Environment (ownership values come from server/.env — see server/.env.example;
 * real environment variables win over the file):
 *   DEV_URL        dev server URL    (default: http://localhost:5173)
 *   STAGING_URL    staging server URL (default: https://staging.<DOMAIN>)
 *   PROD_URL       prod server URL   (default: https://<DOMAIN>)
 *   DOMAIN         prod domain       (environment wins; default: from server/.env)
 *   API_KEY        API key           (environment wins; default: from server/.env)
 */
import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { extname, join, relative } from 'node:path'
import { spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'

const ROOT = fileURLToPath(new URL('.', import.meta.url))
const SCRIPTS_DIR = join(ROOT, 'scripts')
const REQUEST_TIMEOUT_MS = 30_000

// Ownership values (prod domain, API key) come from server/.env — see .env.example.
const SERVER_ENV_PATH = join(ROOT, 'server', '.env')

// Parses one "NAME=value" line without regex, step by step:
//   1. find the first "=" (a line without one, or starting with one, is skipped)
//   2. the name (text before "=", trimmed) must be non-empty and contain only
//      letters, digits and underscores — first character cannot be a digit
//   3. the value is everything after "=", trimmed; one matching pair of
//      surrounding quotes ("..." or '...') is stripped if present
function parseEnvLine(line) {
  const eq = line.indexOf('=')
  if (eq <= 0) return null

  const name = line.slice(0, eq).trim()
  if (name.length === 0) return null
  for (let i = 0; i < name.length; i++) {
    const ch = name[i]
    const isLetter = (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z')
    const isDigit = ch >= '0' && ch <= '9'
    const isUnderscore = ch === '_'
    if (!isLetter && !isUnderscore && !(i > 0 && isDigit)) return null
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

function parseEnvFile(path) {
  const out = {}
  try {
    for (const rawLine of readFileSync(path, 'utf8').split('\n')) {
      // tolerate CRLF line endings
      const line = rawLine.endsWith('\r') ? rawLine.slice(0, -1) : rawLine
      const entry = parseEnvLine(line)
      if (entry) out[entry.name] = entry.value
    }
  } catch {
    // no file — callers fall back to environment variables or fail clearly
  }
  return out
}

const SERVER_ENV = parseEnvFile(SERVER_ENV_PATH)

function resolveBaseUrl(target) {
  if (target === 'dev') return process.env.DEV_URL || 'http://localhost:5173'
  if (target === 'staging') {
    if (process.env.STAGING_URL) return process.env.STAGING_URL
    const domain = process.env.DOMAIN || SERVER_ENV.DOMAIN
    if (domain) return `https://staging.${domain}`
    fail('no staging URL — set STAGING_URL or DOMAIN (environment / server/.env, see server/.env.example)')
  }
  if (process.env.PROD_URL) return process.env.PROD_URL
  const domain = process.env.DOMAIN || SERVER_ENV.DOMAIN
  if (domain) return `https://${domain}`
  fail('no prod URL — set PROD_URL or DOMAIN (environment / server/.env, see server/.env.example)')
}

const CONTENT_TYPES = {
  '.sh': 'application/x-sh',
  '.bash': 'application/x-sh',
  '.zsh': 'application/x-sh',
  '.fish': 'text/plain; charset=utf-8',
  '.ps1': 'text/plain; charset=utf-8',
  '.json': 'application/json',
  '.md': 'text/markdown; charset=utf-8',
}

function fail(message) {
  console.error(`error: ${message}`)
  process.exit(1)
}

const prodDomain = process.env.DOMAIN || SERVER_ENV.DOMAIN
const prodDefault = process.env.PROD_URL || (prodDomain ? `https://${prodDomain}` : '<DOMAIN>')

const USAGE = `Usage: node pushScripts.js --target dev|staging|prod [options]

Options:
  --target <dev|staging|prod>  Target server (required):
      dev      local dev server (DEV_URL, default http://localhost:5173)
      staging  staging server   (STAGING_URL, default https://staging.<DOMAIN>)
      prod     production       (PROD_URL,  default https://<DOMAIN>)
  --os <name>          Only process this OS dir under scripts/
  --dry-run            Compile + list what would be pushed, upload nothing
  --no-compile         Skip the compile step, push files as-is
  -h, --help           Show this help

Environment (ownership values come from server/.env — see server/.env.example;
real environment variables win over the file):
  DEV_URL        dev server URL    (default: ${process.env.DEV_URL || 'http://localhost:5173'})
  STAGING_URL    staging server URL (default: https://staging.<DOMAIN>)
  PROD_URL       prod server URL   (default: ${prodDefault})
  DOMAIN         prod domain       (environment wins; default: from server/.env)
  API_KEY        API key           (environment wins; default: from server/.env)`

function parseArgs(argv) {
  const opts = { target: null, os: null, dryRun: false, compile: true }
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i]
    if (arg === '--target') opts.target = argv[++i]
    else if (arg === '--os') opts.os = argv[++i]
    else if (arg === '--dry-run') opts.dryRun = true
    else if (arg === '--no-compile') opts.compile = false
    else if (arg === '-h' || arg === '--help') {
      console.log(USAGE)
      process.exit(0)
    } else fail(`unknown argument: ${arg}`)
  }
  if (opts.target !== 'dev' && opts.target !== 'staging' && opts.target !== 'prod') {
    fail('--target must be "dev", "staging" or "prod" (see --help)')
  }
  return opts
}

function loadApiKey() {
  if (process.env.API_KEY) return process.env.API_KEY.trim()
  return SERVER_ENV.API_KEY ?? null
}

function listOsDirs() {
  return readdirSync(SCRIPTS_DIR, { withFileTypes: true })
    .filter((entry) => entry.isDirectory() && !entry.name.startsWith('.'))
    .map((entry) => entry.name)
    .sort()
}

function walkFiles(dir) {
  const out = []
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    if (entry.name.startsWith('.')) continue
    const full = join(dir, entry.name)
    if (entry.isDirectory()) out.push(...walkFiles(full))
    else if (entry.isFile()) out.push(full)
  }
  return out.sort()
}

function collectFiles(osName) {
  const osDir = join(SCRIPTS_DIR, osName)
  const files = []
  const functionsDir = join(osDir, 'functions')
  if (existsSync(functionsDir)) files.push(...walkFiles(functionsDir))
  // Catalog profiles shipped to the server: scripts/<os>/profiles/ (e.g.
  // updaters.sh + updaters.fish — installed by `zsc profile install <name>`).
  const profilesDir = join(osDir, 'profiles')
  if (existsSync(profilesDir)) files.push(...walkFiles(profilesDir))
  // Compiled artifact at the OS dir root (cachyos compile.sh writes zsc.sh).
  for (const entry of readdirSync(osDir, { withFileTypes: true })) {
    if (entry.isFile() && !entry.name.startsWith('.') && entry.name.startsWith('zsc.')) {
      files.push(join(osDir, entry.name))
    }
  }
  return files
}

function compileOs(osName) {
  const osDir = join(SCRIPTS_DIR, osName)
  const compileSh = join(osDir, 'compile.sh')
  if (existsSync(compileSh)) {
    console.log(`[compile] ${osName}`)
    const result = spawnSync('bash', [compileSh], { cwd: osDir, stdio: 'inherit' })
    if (result.status !== 0) fail(`compile.sh failed for ${osName} (exit ${result.status})`)
    return
  }
  if (existsSync(join(osDir, 'compile.ps1'))) {
    console.warn(`[warn] ${osName}: compile.ps1 present but PowerShell is unavailable here — pushing without compiling`)
    return
  }
  console.warn(`[warn] ${osName}: no compile script found — pushing files as-is`)
}

async function putFile(baseUrl, apiKey, absPath, dryRun) {
  const relKey = relative(ROOT, absPath).split('\\').join('/')
  // Tolerate a base URL with trailing slashes (plain loop, no regex).
  let base = baseUrl
  while (base.endsWith('/')) base = base.slice(0, -1)
  const url = `${base}/${relKey.split('/').map(encodeURIComponent).join('/')}`
  const contentType = CONTENT_TYPES[extname(absPath).toLowerCase()] ?? 'application/octet-stream'
  const body = readFileSync(absPath)

  if (dryRun) {
    console.log(`[dry-run] PUT ${relKey} -> ${url} (${body.length} B, ${contentType})`)
    return { ok: true }
  }

  try {
    const res = await fetch(url, {
      method: 'PUT',
      headers: { 'X-API-Key': apiKey, 'Content-Type': contentType },
      body,
      signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
    })
    if (res.ok) return { ok: true }
    const detail = (await res.text().catch(() => '')).slice(0, 200)
    return { ok: false, error: `HTTP ${res.status} ${res.statusText}${detail ? ` — ${detail}` : ''}` }
  } catch (err) {
    return { ok: false, error: err instanceof Error ? err.message : String(err) }
  }
}

async function main() {
  const opts = parseArgs(process.argv.slice(2))
  const baseUrl = resolveBaseUrl(opts.target)
  const apiKey = loadApiKey()
  if (!apiKey) fail('no API key — set API_KEY in the environment or in server/.env (see server/.env.example)')
  if (!existsSync(SCRIPTS_DIR)) fail(`no scripts directory at ${SCRIPTS_DIR}`)

  let osDirs = listOsDirs()
  if (opts.os) {
    osDirs = osDirs.filter((name) => name === opts.os)
    if (osDirs.length === 0) fail(`no such OS dir under scripts/: ${opts.os}`)
  }
  if (osDirs.length === 0) fail('no OS dirs found under scripts/')

  console.log(`target: ${opts.target} (${baseUrl})`)
  if (opts.compile) {
    for (const name of osDirs) compileOs(name)
  }

  // Collect after compiling so fresh artifacts are included.
  const files = [...new Set(osDirs.flatMap(collectFiles))].sort()
  if (files.length === 0) fail('nothing to push — no files found under scripts/')

  let ok = 0
  const failures = []
  for (const absPath of files) {
    const rel = relative(ROOT, absPath).split('\\').join('/')
    const result = await putFile(baseUrl, apiKey, absPath, opts.dryRun)
    if (result.ok) {
      ok++
      if (!opts.dryRun) console.log(`[ok] ${rel}`)
    } else {
      failures.push({ rel, error: result.error })
      console.error(`[fail] ${rel} — ${result.error}`)
    }
  }

  console.log(`\n${opts.dryRun ? 'planned' : 'pushed'}: ${ok}/${files.length} file(s) to ${opts.target}`)
  if (failures.length > 0) process.exit(1)
}

main()
