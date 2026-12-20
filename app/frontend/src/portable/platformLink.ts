export function platformLogin(input: string, localOrigin: string): string | undefined {
  const value = input.trim()
  if (!/^https?:\/\/[^/]/i.test(value) || /[\s\\@?#]/.test(value)) return
  try {
    const url = new URL(value)
    if (url.username || url.password || url.origin === localOrigin || url.port === '0') return
    if (url.pathname !== '/' && url.pathname !== '/login') return
    return url.origin + '/login'
  } catch {
    return
  }
}
