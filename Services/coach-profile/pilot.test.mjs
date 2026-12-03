import test from 'node:test'
import assert from 'node:assert/strict'
import { digest, pilotHandler, validSummary } from './pilot.mjs'

export const athlete = {id:'a'.repeat(64),name:'Test runner'}
export const run = {id:'12345678-abcd-4012-9012-123456789abc',capturedAt:'2026-12-03T08:00:00Z',
  movement:{at5:1.4,at10:2.2,at20:3.8},cameraFromZero:{at5:1.1,at10:1.9,at20:3.5},
  gateFromZero:{at5:1.12,at20:3.54},model:'fixture',analysis:'v1',flags:[],demo:true}
const body = {version:1,athlete,run}
const facts = {version:1,phases:['start5','five10','ten20'].map((phase,i)=>({
  phase,latestMS:1000+i*100,medianMS:1100,priorCount:3})),anglesAt5m:[]}
const draft = {strength:'start5',priority:'ten20',experiment:'ten20',inspect:null}
const token = 'k'.repeat(43)
async function call(fn,data,path='/v1/profile',headers={}) {
  const h = {authorization:'Bearer '+token,...headers}
  const req = {path,method:'POST',get:k=>h[k.toLowerCase()],is:()=>true,
    rawBody:Buffer.from(JSON.stringify(data)),body:data}
  const res = {set(){return this},status(n){this.code=n;return this},json(x){return {code:this.code,body:x}}}
  return fn(req,res)
}

test('summary contract admits partial gate measurements and withholds unrequested fields',()=>{
  assert.ok(validSummary(body))
  assert.ok(validSummary({version:1,athlete}))
  for (const b of [{...body,coach:'other'},{...body,athlete:{...athlete,birthDate:'2000'}},
    {...body,run:{...run,rawPose:[]}},{...body,run:{...run,gateFromZero:{at5:1.5,at20:1}}},
    {...body,run:{...run,cameraFromZero:{at5:null}}},{...body,run:{...run,id:'../bad'}}]) assert.equal(validSummary(b),false)
})

test('sync routes validate the invite and bind all writes to its coach',async()=>{
  let saved
  const fn=pilotHandler('sync',{coach:async hash=>hash===digest(token)?'coachA':null,
    save:async(...args)=>{saved=args}})
  assert.equal((await call(fn,body,'/v1/summaries',{authorization:'Bearer '+'z'.repeat(43)})).code,401)
  assert.equal((await call(fn,body,'/v1/summaries',{authorization:''})).code,401)
  assert.equal((await call(fn,{...body,video:'x'},'/v1/summaries')).code,422)
  assert.equal((await call(fn,{...body,video:'x'.repeat(9000)},'/v1/summaries')).code,413)
  assert.equal((await call(fn,body)).code,404)
  assert.equal(saved,undefined)
  assert.equal((await call(fn,body,'/v1/summaries')).code,200)
  assert.deepEqual(saved,['coachA',body])
})

test('profile forwards evidence alone and records checked results under the athlete and run',async()=>{
  let stored
  const store={coach:async()=>'coachA',reserve:async()=>({granted:true}),
    finish:async(coach,id,ticket,v)=>{stored=v}}
  const fn=pilotHandler('profile',store,async actual=>{assert.deepEqual(actual,facts);return draft},'test-model')
  assert.equal((await call(fn,facts,'/v1/profile',{'x-speedapp-athlete':athlete.id})).code,422)
  const response=await call(fn,facts,'/v1/profile',{'x-speedapp-athlete':athlete.id,'x-speedapp-run':run.id})
  assert.deepEqual(response,{code:200,body:draft})
  assert.equal(stored.athleteID,athlete.id)
  assert.equal(stored.runID,run.id)
  assert.equal(stored.status,'complete')
  assert.deepEqual(stored.evidence,facts)
  assert.equal(stored.model,'test-model')
})

test('cached, quota, upstream and storage failures have distinct outcomes',async()=>{
  const base={coach:async()=>'coachA',reserve:async()=>({granted:true}),finish:async()=>{}}
  const handler = (store,generate) => pilotHandler('profile',{...base,...store},generate,'test')
  assert.equal((await call(handler({reserve:async()=>({draft})}),facts)).code,200)
  assert.equal((await call(handler({reserve:async()=>({})}),facts)).code,429)
  let state
  assert.equal((await call(handler({finish:async(c,id,t,v)=>{state=v.status}},async()=>({...draft,strength:'ten20'})),facts)).code,502)
  assert.equal(state,'failed')
  assert.equal((await call(handler({finish:async()=>{throw Error()}},async()=>draft),facts)).code,503)
})
