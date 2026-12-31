import { verify } from 'node:crypto'
import { readFileSync as read } from 'node:fs'

// Verify the exact bytes Sparkle signed. Never reformat the XML on its way to the website.
export function checkFeed(feed, publicKey, expectedURL, archive) {
  const key = { key: { kty: 'OKP', crv: 'Ed25519', x: Buffer.from(publicKey.trim(), 'base64').toString('base64url') }, format: 'jwk' }
  const offset = feed.lastIndexOf('<!-- sparkle-signatures:')
  const trailer = feed.subarray(offset).toString().match(/^<!-- sparkle-signatures:\nedSignature: (\S+)\nlength: (\d+)\n-->\s*$/)
  const content = feed.subarray(0, offset)
  if (!trailer || Number(trailer[2]) !== offset || !verify(null, content, key, Buffer.from(trailer[1], 'base64'))) {
    throw new Error('Invalid Sparkle feed signature')
  }
  const xml = content.toString()
  if (!xml.includes('<sparkle:bundleIdentifier>app.underduck.Underduck</sparkle:bundleIdentifier>')) throw new Error('Wrong app identifier')
  const items = xml.match(/<enclosure\b[^>]*>/g) ?? []
  if (!items.length && !archive && expectedURL?.endsWith('/Underduck-0.2.2.zip')) return
  if (items.length !== 1 || !items[0].includes('url="' + expectedURL + '"')) throw new Error('Update and download URLs differ')
  if (archive) {
    const signature = items[0].match(/sparkle:edSignature="([^"]+)"/)?.[1]
    if (!signature || !verify(null, archive, key, Buffer.from(signature, 'base64'))) throw new Error('Invalid update ZIP signature')
  }
}

export const updateKey = read(new URL('update-key.txt', import.meta.url), 'utf8')
