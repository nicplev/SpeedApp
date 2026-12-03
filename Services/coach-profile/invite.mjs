// Run on an administrator's workstation. Paste a generated password through the hidden prompt below.
import { initializeApp, deleteApp } from 'firebase-admin/app'
import { getFirestore, FieldValue } from 'firebase-admin/firestore'
import { digest } from './pilot.mjs'

const coachId=process.argv[2]
if (!coachId || !/^[a-zA-Z0-9_-]{1,80}$/.test(coachId) || process.stdin.isTTY) {
  throw Error('Supply a coach ID and pipe a 32–128 character URL-safe random token through standard input.')
}
let input=''
for await (const chunk of process.stdin) {
  input+=chunk.toString()
  if (input.length>132) throw Error('Invalid token length.')
}
const token=input.trim()
if (!/^[A-Za-z0-9_-]{32,128}$/.test(token)) throw Error('Invalid token format.')
const app=initializeApp({projectId:'speedapp-pilot-au'})
try {
  const db=getFirestore(app)
  await db.collection('coachInvites').doc(digest(token)).create({coachId,enabled:true,createdAt:FieldValue.serverTimestamp()})
  console.log('Invitation registered for '+coachId+'.')
  await db.terminate()
} finally { await deleteApp(app) }
