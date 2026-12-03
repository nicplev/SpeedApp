// Firebase HTTP contract. All document paths are derived from an authenticated invite.
import { createHash, randomUUID } from 'node:crypto'
import { validEvidence, validDraft } from './server.mjs'

export const digest = value => createHash('sha256').update(value).digest('hex')
const athleteKey = value => typeof value === 'string' && /^[a-f0-9]{64}$/.test(value)
const uuid = value => typeof value === 'string' && /^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(value)
const record = value => value !== null && typeof value === 'object' && !Array.isArray(value)
const fields = (value, allowed) => record(value) && Object.keys(value).every(key => allowed.includes(key))
const short = (value, max) => typeof value === 'string' && value.length <= max
const seconds = value => Number.isFinite(value) && value > 0 && value <= 600
const allowedTimes = ['at5','at10','at20']

function splits(value, ordered) {
  if (!fields(value, allowedTimes)) return false
  const times = allowedTimes.filter(key => key in value).map(key => value[key])
  return times.every(seconds) && (!ordered || times.every((n,i) => !i || n > times[i-1]))
}

export function validSummary(body) {
  if (!fields(body,['version','athlete','run']) || body.version !== 1) return false
  const a = body.athlete
  if (!fields(a,['id','name']) || !athleteKey(a.id) || !short(a.name,200) || !a.name.trim()) return false
  if (!('run' in body)) return true
  const r = body.run
  if (!fields(r,['id','sessionID','capturedAt','movement','cameraFromZero','cameraFlying','gateFromZero','peakMPS','model','analysis','flags','demo'])) return false
  return uuid(r.id) && (r.sessionID === undefined || uuid(r.sessionID)) &&
    short(r.capturedAt,32) && /^\d{4}-\d\d-\d\dT.*Z$/.test(r.capturedAt) && Number.isFinite(Date.parse(r.capturedAt)) &&
    splits(r.movement,false) && splits(r.cameraFromZero,true) && splits(r.gateFromZero,true) &&
    (r.cameraFlying === undefined || (fields(r.cameraFlying,['fiveToTen','tenToTwenty']) &&
      Object.values(r.cameraFlying).every(seconds))) &&
    (r.peakMPS === undefined || Number.isFinite(r.peakMPS) && r.peakMPS >= 0 && r.peakMPS <= 100) &&
    typeof r.demo === 'boolean' && short(r.model,150) && short(r.analysis,150) &&
    Array.isArray(r.flags) && r.flags.length <= 40 && r.flags.every(flag => short(flag,64))
}

const stable = obj => Array.isArray(obj) ? obj.map(stable) : record(obj)
  ? Object.fromEntries(Object.keys(obj).sort().map(k => [k,stable(obj[k])])) : obj

export function pilotHandler(kind, store, makeDraft, model) {
  const route = kind === 'sync' ? '/v1/summaries' : '/v1/profile'
  return async (req,res) => {
    const reply = (status,body) => res.set('Cache-Control','no-store').status(status).json(body)
    if (req.method !== 'POST' || req.path !== route) return reply(404,{error:'unknown_route'})
    const token = /^Bearer ([A-Za-z0-9_-]{32,128})$/.exec(req.get('Authorization') ?? '')?.[1]
    if (!token) return reply(401,{error:'unauthorized'})
    if (!req.is('application/json')) return reply(415,{error:'json_required'})
    if (!Buffer.isBuffer(req.rawBody) || req.rawBody.length > 8192) return reply(413,{error:'invalid_size'})
    try {
      const coach = await store.coach(digest(token))
      if (!coach) return reply(401,{error:'unauthorized'})
      const body = req.body
      if (kind === 'sync') {
        if (!validSummary(body)) return reply(422,{error:'invalid_summary'})
        await store.save(coach,body)
        return reply(200,{saved:true})
      }
      if (!validEvidence(body)) return reply(422,{error:'invalid_evidence'})
      const athleteID = req.get('X-SpeedApp-Athlete')
      const runID = req.get('X-SpeedApp-Run')
      if ((athleteID !== undefined || runID !== undefined) && !(athleteKey(athleteID) && uuid(runID))) {
        return reply(422,{error:'invalid_reference'})
      }
      const ref = athleteID ? {athleteID,runID:runID.toLowerCase()} : {}
      const id = digest(JSON.stringify(stable({ref,body,model,version:1})))
      const ticket = randomUUID()
      const result = await store.reserve(coach,id,ticket)
      if (result.draft) return validDraft(result.draft,body) ? reply(200,result.draft) : reply(503,{error:'stored_draft_invalid'})
      if (!result.granted) return reply(429,{error:'pilot_limit_or_in_progress'})
      let draft
      try {
        draft = await makeDraft(body)
        if (!validDraft(draft,body)) throw Error('unsupported draft')
      } catch {
        await store.finish(coach,id,ticket,{status:'failed'})
        return reply(502,{error:'profile_unavailable'})
      }
      await store.finish(coach,id,ticket,{status:'complete',...ref,evidence:body,draft,model,version:1})
      return reply(200,draft)
    } catch {
      return reply(503,{error:'storage_unavailable'})
    }
  }
}
