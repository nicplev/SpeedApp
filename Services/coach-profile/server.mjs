// A private, coach-initiated pilot. The app sends only the evidence shape below.
import { createServer } from 'node:http'
import { createHash, timingSafeEqual } from 'node:crypto'
import { pathToFileURL } from 'node:url'

const phases = ['start5', 'five10', 'ten20']
const joints = ['knee', 'elbow']
const experiments = [...phases, 'repeatProtocol']
const exact = (o, keys) => o !== null && typeof o === 'object' && !Array.isArray(o) &&
  Object.keys(o).sort().join('|') === [...keys].sort().join('|')
const integer = (x, low, high) => Number.isInteger(x) && x >= low && x <= high
const unique = list => new Set(list).size === list.length
const option = values => ({type: ['string','null'], enum: [...values, null]})
const schema = {
  type: 'object', additionalProperties: false,
  properties: {strength: option(phases), priority: option(phases), experiment: {type: 'string', enum: experiments}, inspect: option(joints)},
  required: ['strength', 'priority', 'experiment', 'inspect']
}

export function validEvidence(e) {
  if (!exact(e, ['version','phases','anglesAt5m']) || e.version !== 1 || !Array.isArray(e.phases) ||
      e.phases.length !== 3 || !Array.isArray(e.anglesAt5m) || e.anglesAt5m.length > 4) return false
  if (!e.phases.every(p => exact(p, ['phase','latestMS','medianMS','priorCount']) && phases.includes(p.phase) &&
      integer(p.latestMS,1,60000) && integer(p.medianMS,1,60000) && integer(p.priorCount,2,8))) return false
  if (!unique(e.phases.map(p=>p.phase)) || new Set(e.phases.map(p=>p.priorCount)).size !== 1) return false
  return e.anglesAt5m.every(a => exact(a,['joint','side','degrees']) && joints.includes(a.joint) &&
    ['left','right'].includes(a.side) && integer(a.degrees,0,180)) &&
    unique(e.anglesAt5m.map(a=>a.side+a.joint))
}

export function validDraft(d, e) {
  if (!exact(d, schema.required) || !experiments.includes(d.experiment)) return false
  const faster = e.phases.filter(p => p.latestMS < p.medianMS)
  const slower = e.phases.filter(p => p.latestMS > p.medianMS)
  const matches = (key, group) => group.length ? group.some(p => p.phase === d[key]) : d[key] === null
  return matches('strength', faster) && matches('priority', slower) &&
    (d.experiment === 'repeatProtocol' || d.experiment === d.priority) &&
    (d.inspect === null || e.anglesAt5m.some(a => a.joint === d.inspect))
}

export async function generate(evidence, config, send = fetch) {
  const response = await send('https://api.openai.com/v1/responses', {
    method:'POST', redirect:'error', signal:AbortSignal.timeout(25000),
    headers:{Authorization:'Bearer '+config.key, 'Content-Type':'application/json'},
    body: JSON.stringify({model:config.model, store:false, max_output_tokens:900,
      instructions:'You assist a sprint coach. Compare the latest split with the athlete’s prior median for each phase. Select one observed faster split for strength and one slower split for priority, preferring a larger proportional difference when informative. Use null when that direction has no evidence. A difference may be measurement noise. Select a repeatable experiment for the priority phase or repeatProtocol. An optional joint selection requests inspection of the 5 m video frame only. Projected angles cannot establish weakness, injury, asymmetry or ideal technique. Only select a joint present in anglesAt5m.',
      input:JSON.stringify(evidence), text:{format:{type:'json_schema',name:'coach_review_v1',strict:true,schema}}})
  })
  if (!response.ok) throw Error('upstream')
  const result = await response.json()
  if (result.status !== 'completed') throw Error('incomplete')
  const parts = (result.output ?? []).filter(item=>item.type === 'message').flatMap(item=>item.content ?? [])
  if (parts.some(x=>x.type === 'refusal')) throw Error('refusal')
  const messages = parts.filter(x=>x.type === 'output_text')
  if (messages.length !== 1) throw Error('missing output')
  const draft = JSON.parse(messages[0].text)
  if (!validDraft(draft,evidence)) throw Error('unsupported selection')
  return draft
}

const digest = value => createHash('sha256').update(value).digest()

export function handler(config, makeDraft = generate, now = Date.now) {
  const keys = config.tokens.map(digest)
  const usage = new Map()
  let active = 0
  return async (req,res) => {
    const finish = (code,data) => {
      res.writeHead(code, {'Content-Type':'application/json','Cache-Control':'no-store'})
      res.end(JSON.stringify(data))
    }
    if (req.url !== '/v1/profile' || req.method !== 'POST') return finish(404,{error:'unknown_route'})
    const header = req.headers.authorization ?? ''
    const supplied = digest(header.startsWith('Bearer ') ? header.slice(7) : '')
    const coach = keys.findIndex(value => timingSafeEqual(value,supplied))
    if (coach < 0) return finish(401,{error:'unauthorized'})
    if (req.headers['content-type']?.split(';')[0] !== 'application/json') return finish(415,{error:'json_required'})
    let bytes = 0
    const chunks = []
    try {
      for await (const chunk of req) {
        bytes += chunk.length
        if (bytes > 8192) return finish(413,{error:'too_large'})
        chunks.push(chunk)
      }
    } catch { return finish(400,{error:'read_failed'}) }
    let evidence
    try { evidence = JSON.parse(Buffer.concat(chunks).toString()) } catch { return finish(400,{error:'invalid_json'}) }
    if (!validEvidence(evidence)) return finish(422,{error:'invalid_evidence'})
    const date = new Date(now()).toISOString().slice(0,10)
    const quota = usage.get(coach)
    const count = quota?.date === date ? quota.count : 0
    if (count >= config.daily || active >= 2) return finish(429,{error:'pilot_limit'})
    usage.set(coach,{date,count:count+1})
    active++
    try {
      const draft = await makeDraft(evidence, config)
      if (!validDraft(draft,evidence)) throw Error('invalid')
      return finish(200,draft)
    } catch { return finish(502,{error:'profile_unavailable'}) }
    finally { active-- }
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const config = {key:process.env.OPENAI_API_KEY, model:process.env.OPENAI_MODEL, daily:10,
    tokens:(process.env.COACH_TOKENS ?? '').split(',').map(t=>t.trim()).filter(Boolean)}
  if (!config.key || !config.model || !config.tokens.length || config.tokens.some(t=>t.length < 32) || !unique(config.tokens)) {
    throw Error('Set OPENAI_API_KEY, OPENAI_MODEL and unique COACH_TOKENS (at least 32 characters each).')
  }
  const server = createServer({requestTimeout:30000,headersTimeout:10000},handler(config))
  server.listen(Number(process.env.PORT ?? 8080))
}
