/**
 * Plain-string helpers instead of regular expressions (repo-wide style rule,
 * see root AGENTS.md). Every check here is an ordinary loop, so it can be
 * read, stepped through in a debugger, and reasoned about without regex
 * syntax.
 */

// Constant-time string comparison, so response timing can't leak the key.
export function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false
  let mismatch = 0
  for (let i = 0; i < a.length; i++) mismatch |= a.charCodeAt(i) ^ b.charCodeAt(i)
  return mismatch === 0
}

// True when `s` is non-empty and every character of `s` is in `allowed`.
export function isOnlyChars(s: string, allowed: string): boolean {
  if (s.length === 0) return false
  for (const ch of s) {
    if (!allowed.includes(ch)) return false
  }
  return true
}

// True when the first character is a letter or a digit (no dotfiles, no
// leading dash/underscore/dot — same rule the old key regex enforced).
export function startsAlphanumeric(s: string): boolean {
  const first = s[0]
  return (
    (first >= 'a' && first <= 'z') ||
    (first >= 'A' && first <= 'Z') ||
    (first >= '0' && first <= '9')
  )
}