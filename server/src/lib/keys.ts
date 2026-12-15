/**
 * The write-key policy: keys double as public URLs, so they must stay
 * path-safe. Plain character loops — no regex (repo-wide style rule).
 */
import { isOnlyChars, startsAlphanumeric } from './strings.ts'

// The characters allowed inside one URL path segment (keys double as URLs).
const SEGMENT_CHARS = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-'

// The write-key policy, spelled out segment by segment: a key is one or more
// "/"-separated segments; each segment must be non-empty (no "a//b", no
// leading/trailing "/"), use only SEGMENT_CHARS, and start alphanumeric.
// Together these reject dotfiles ("../", ".hidden") and traversal-ish names
// ("..", "a/..") by construction.
export function isValidKey(key: string): boolean {
  for (const segment of key.split('/')) {
    if (segment.length === 0) return false
    if (!isOnlyChars(segment, SEGMENT_CHARS)) return false
    if (!startsAlphanumeric(segment)) return false
  }
  return true
}

// Key policy for writes: keys double as public URLs, so they must stay
// path-safe — see `isValidKey` above (the policy in code, no regex).
export const KEY_MAX_LENGTH = 200