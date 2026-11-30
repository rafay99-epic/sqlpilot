// osascript -l JavaScript editor-connection.js <settings.json> <profile JSON> [check]
// Prints updated or unchanged; with check, writes nothing and prints current, stale or missing.
ObjC.import('Foundation')
function run(argv) {
  const [path, profileJson, mode] = argv
  const profile = JSON.parse(profileJson)
  const fm = $.NSFileManager.defaultManager
  const text = fm.fileExistsAtPath(path)
    ? $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null).js : ''
  // settings.json is JSONC (comments, trailing commas); a JS object literal accepts both.
  const settings = text.trim() ? Function('return (' + text + '\n)')() : {}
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
