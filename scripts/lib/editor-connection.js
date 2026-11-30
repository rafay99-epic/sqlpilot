// osascript -l JavaScript editor-connection.js <settings.json> <profile JSON> [check]
// Prints updated or unchanged; with check, writes nothing and prints current, stale or missing.
ObjC.import('Foundation')

// settings.json is JSONC. Parsed, never evaluated: drop comments, then trailing commas, outside strings.
function parseJsonc(text) {
  const pass = (src, skip) => {
    let out = '', i = 0
    while (i < src.length) {
      if (src[i] === '"') {
        let j = i + 1
        while (j < src.length && src[j] !== '"') j += src[j] === '\\' ? 2 : 1
        out += src.slice(i, j + 1); i = j + 1
      } else {
        const n = skip(src, i)
        if (n > i) i = n; else out += src[i++]
      }
    }
    return out
  }
  const noComments = pass(text, (s, i) => {
    if (s.startsWith('//', i)) { const e = s.indexOf('\n', i); return e < 0 ? s.length : e }
    if (s.startsWith('/*', i)) { const e = s.indexOf('*/', i + 2); return e < 0 ? s.length : e + 2 }
    return i
  })
  const trailing = /\s*[}\]]/y
  return JSON.parse(pass(noComments, (s, i) => {
    if (s[i] !== ',') return i
    trailing.lastIndex = i + 1
    return trailing.test(s) ? i + 1 : i
  }))
}

function run(argv) {
  const [path, profileJson, mode] = argv
  const profile = JSON.parse(profileJson)
  const fm = $.NSFileManager.defaultManager
  const text = fm.fileExistsAtPath(path)
    ? $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null).js : ''
  const settings = text.trim() ? parseJsonc(text) : {}
  const list = settings['mssql.connections'] || []
  const current = list.find(c => c.profileName === profile.profileName)
  if (mode === 'check') {
    if (!current) return 'missing'
    // The extension moves the password to the Keychain and leaves "".
    const stale = current.server !== profile.server || current.user !== profile.user
      || (current.password && current.password !== profile.password)
    return stale ? 'stale' : 'current'
  }
  if (current && JSON.stringify(current) === JSON.stringify(profile)) return 'unchanged'
  // Back up the original once; later runs must not overwrite it with our own edits.
  if (text.trim() && !fm.fileExistsAtPath(path + '.bak-sqlserver-setup')) $(text).writeToFileAtomicallyEncodingError(path + '.bak-sqlserver-setup', true, $.NSUTF8StringEncoding, null)
  settings['mssql.connections'] = [...list.filter(c => c.profileName !== profile.profileName), profile]
  // The extension drops connections whose groupId names no existing group.
  const groups = settings['mssql.connectionGroups'] || []
  if (!groups.some(g => g.id === 'ROOT')) settings['mssql.connectionGroups'] = [...groups, { name: 'ROOT', id: 'ROOT' }]
  $(JSON.stringify(settings, null, 2) + '\n').writeToFileAtomicallyEncodingError(path, true, $.NSUTF8StringEncoding, null)
  return 'updated'
}
