// SQLPILOT_NAME=.. SQLPILOT_PORT=.. SQLPILOT_PASSWORD=.. SQLPILOT_PROFILE=.. osascript -l JavaScript editor-connection.js <settings.json> [check]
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
  const [path, mode] = argv
  const env = name => ObjC.unwrap($.NSProcessInfo.processInfo.environment.objectForKey(name)) || ''
  const container = env('SQLPILOT_NAME')
  const profile = {
    id: `sqlserver-mac-${container}`, groupId: 'ROOT', profileName: env('SQLPILOT_PROFILE') || 'Local SQL Server',
    server: `localhost,${env('SQLPILOT_PORT')}`, authenticationType: 'SqlLogin', user: 'sa',
    password: env('SQLPILOT_PASSWORD'), savePassword: true, database: 'master', encrypt: 'Mandatory',
    trustServerCertificate: true, containerName: container,
  }
  const asList = value => Array.isArray(value) ? value : []
  const fm = $.NSFileManager.defaultManager
  const text = fm.fileExistsAtPath(path)
    ? $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null).js : ''
  const settings = text.trim() ? parseJsonc(text) : {}
  const list = asList(settings['mssql.connections'])
  const current = list.find(c => c && c.profileName === profile.profileName)
  // The extension moves the password to the Keychain and leaves "".
  const isCurrent = current && current.id === profile.id && current.server === profile.server
    && current.user === profile.user && (!current.password || current.password === profile.password)
  if (mode === 'check') return !current ? 'missing' : isCurrent ? 'current' : 'stale'
  if (isCurrent) return 'unchanged'
  // Back up the original once; later runs must not overwrite it with our own edits.
  if (text.trim() && !fm.fileExistsAtPath(path + '.bak-sqlserver-setup')) $(text).writeToFileAtomicallyEncodingError(path + '.bak-sqlserver-setup', true, $.NSUTF8StringEncoding, null)
  settings['mssql.connections'] = [...list.filter(c => c && c.profileName !== profile.profileName), profile]
  // The extension drops connections whose groupId names no existing group.
  const groups = asList(settings['mssql.connectionGroups'])
  if (!groups.some(g => g.id === 'ROOT')) settings['mssql.connectionGroups'] = [...groups, { name: 'ROOT', id: 'ROOT' }]
  $(JSON.stringify(settings, null, 2) + '\n').writeToFileAtomicallyEncodingError(path, true, $.NSUTF8StringEncoding, null)
  return 'updated'
}
