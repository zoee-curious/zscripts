/// <reference types="node" />
import { readFileSync } from 'node:fs'
import { fileURLToPath, URL as NodeURL } from 'node:url'
import { bindings, defineConfig } from 'cf/config'
import * as entrypoint from './src/index.ts' with { type: 'cf-worker' }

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
  for (const line of text.split(/\r?\n/)) {
    const match = /^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$/.exec(line)
    if (!match) continue
    let value = match[2].trim()
    if (/^(".*"|'.*')$/.test(value)) value = value.slice(1, -1)
    out[match[1]] = value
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
