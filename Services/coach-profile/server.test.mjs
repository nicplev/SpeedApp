import test from 'node:test'
import assert from 'node:assert/strict'
import {Readable} from 'node:stream'
import {generate,handler,validEvidence,validDraft} from './server.mjs'

const config = {key:'fixture-provider',model:'fixture-model',tokens:['fixture-coach'],daily:2}
const phases = ['start5','five10','ten20'].map((phase,i)=>({phase,latestMS:1000+i*50,medianMS:1050,priorCount:3}))
const evidence = {version:1,phases,anglesAt5m:[{joint:'knee',side:'left',degrees:85}]}
const correct = {strength:'start5',priority:'ten20',experiment:'ten20',inspect:'knee'}

function call(app, payload=evidence, options={}) {
  const req = Readable.from([Buffer.from(typeof payload==='string'?payload:JSON.stringify(payload))])
  Object.assign(req,{url:'/v1/profile',method:'POST',headers:{authorization:'Bearer fixture-coach','content-type':'application/json'}},options)
  return new Promise(resolve=>{
    const res={writeHead(status){this.status=status},end(body){resolve({status:this.status,body:JSON.parse(body)})}}
    app(req,res)
  })
}

test('only the bounded numeric measurement contract is admitted',()=>{
  assert.ok(validEvidence(evidence))
  for(const change of [{name:'athlete'}, {version:2}, {phases:[phases[0],phases[0],phases[1]]},
    {anglesAt5m:[{...evidence.anglesAt5m[0],degrees:181}]},{phases:[{...phases[0],priorCount:1},...phases.slice(1)]}])
    assert.equal(validEvidence({...evidence,...change}),false)
})

test('a draft must cite supported directions, experiments and available joints',()=>{
  assert.ok(validDraft(correct,evidence))
  for(const unsupported of [{strength:'ten20'},{priority:null},{inspect:'elbow'},{experiment:'start5'},{notes:'invented'}])
    assert.equal(validDraft({...correct,...unsupported},evidence),false)
  assert.ok(validDraft({strength:null,priority:null,experiment:'repeatProtocol',inspect:null},
    {...evidence, phases:phases.map(p=>({...p,latestMS:p.medianMS}))}))
})

test('responses API request has explicit retention, schema, and no coach credential',async()=>{
  const result=await generate(evidence,config,async(url,request)=>{
    assert.equal(url,'https://api.openai.com/v1/responses')
    assert.equal(request.headers.Authorization,'Bearer fixture-provider')
    const body=JSON.parse(request.body)
    assert.equal(body.store,false)
    assert.equal(body.text.format.strict,true)
    assert.deepEqual(JSON.parse(body.input),evidence)
    assert.ok(!request.body.includes(config.tokens[0]))
    return {ok:true,json:async()=>({status:'completed',output:[{type:'message',content:[{type:'output_text',text:JSON.stringify(correct)}]}]})}
  })
  assert.deepEqual(result,correct)
})

test('incomplete, refused and invalid provider outputs fail closed',async()=>{
  for(const result of [{status:'incomplete'}, {status:'completed',output:[{type:'message',content:[{type:'refusal'}]}]},
    {status:'completed',output:[{type:'message',content:[{type:'output_text',text:'{}'}]}]}]) {
    await assert.rejects(generate(evidence,config,async()=>({ok:true,json:async()=>result})))
  }
})

test('handler rejects unauthorised, oversized and unexpected requests before calling the provider',async()=>{
  let calls=0
  const app=handler(config,async()=>{calls++;return correct})
  assert.equal((await call(app,evidence,{headers:{}})).status,401)
  assert.equal((await call(app,'z'.repeat(9000))).status,413)
  assert.equal((await call(app,{...evidence,rawVideo:'fixture'})).status,422)
  assert.equal((await call(app,'{')).status,400)
  assert.equal(calls,0)
  assert.deepEqual(await call(app),{status:200,body:correct})
})

test('invitation quota resets on the next UTC day; upstream failure returns local fallback status',async()=>{
  let clock=0
  const app=handler({...config,daily:1},async()=>correct,()=>clock)
  assert.equal((await call(app)).status,200)
  assert.equal((await call(app)).status,429)
  clock+=86400000
  assert.equal((await call(app)).status,200)
  const failed=handler(config,async()=>{throw Error('provider secret detail')})
  assert.deepEqual(await call(failed),{status:502,body:{error:'profile_unavailable'}})
})
