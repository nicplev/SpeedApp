import test from 'node:test'
import assert from 'node:assert/strict'
import { initializeApp, deleteApp } from 'firebase-admin/app'
import { getFirestore } from 'firebase-admin/firestore'
import { pilotStore } from './store.mjs'
import { digest } from './pilot.mjs'

const host=process.env.FIRESTORE_EMULATOR_HOST
test('Firestore isolates coaches, blocks device access and preserves durable quotas and cached drafts',
  {skip:!host},async t=>{
    assert.ok(['127.0.0.1','localhost'].includes(host.split(':')[0]))
    const projectId='demo-speedapp'
    const app=initializeApp({projectId},'pilot-test')
    const db=getFirestore(app)
    t.after(async()=>{await db.terminate();await deleteApp(app)})
    let now=Date.UTC(2026,0,1)
    const store=pilotStore(db,()=>now)
    const hash=digest('fictional-invite')
    const invite=db.collection('coachInvites').doc(hash)
    await invite.set({coachId:'alpha',enabled:true})
    assert.equal(await store.coach(hash),'alpha')
    await invite.update({enabled:false})
    assert.equal(await store.coach(hash),null)
    const athlete={id:'a'.repeat(64),name:'Fixture'}
    const run={id:'12345678-abcd-4012-9012-123456789abc',gateFromZero:{at20:3.8}}
    await Promise.all(['alpha','beta'].map(coach=>store.save(coach,{athlete,run})))
    await store.save('alpha',{athlete:{...athlete,name:'Renamed'},run:{...run,gateFromZero:{at20:3.7}}})
    const athletes=coach=>db.doc('coaches/'+coach+'/athletes/'+athlete.id)
    assert.equal((await athletes('alpha').get()).data().name,'Renamed')
    assert.equal((await athletes('alpha').collection('runs').get()).size,1)
    assert.equal((await athletes('beta').collection('runs').doc(run.id).get()).data().gateFromZero.at20,3.8)
    const rest='http://'+host+'/v1/projects/'+projectId+'/databases/(default)/documents/'
    assert.equal((await fetch(rest+athletes('alpha').path)).status,403)
    assert.equal((await fetch(rest+'coachInvites/'+hash,{method:'PATCH',headers:{'Content-Type':'application/json'},
      body:JSON.stringify({fields:{enabled:{booleanValue:true}}})})).status,403)
    const pairs=await Promise.all(['one','two'].map(ticket=>store.reserve('alpha','same',ticket)))
    assert.equal(pairs.filter(p=>p.granted).length,1)
    const winner=pairs[0].granted?'one':'two'
    await store.finish('alpha','same',winner,{status:'complete',draft:{test:true}})
    assert.deepEqual(await store.reserve('alpha','same','retry'),{draft:{test:true}})
    for(let i=1;i<10;i++) assert.equal((await store.reserve('alpha','other'+i,'ticket')).granted,true)
    assert.deepEqual(await pilotStore(db,()=>now).reserve('alpha','extra','ticket'),{})
    assert.equal((await store.reserve('beta','extra','a')).granted,true)
    now+=100000
    assert.equal((await store.reserve('beta','extra','b')).granted,true)
    await assert.rejects(store.finish('beta','extra','a',{status:'failed'}))
    now+=86400000
    assert.equal((await store.reserve('alpha','extra','ticket')).granted,true)
  })

test('both exported Firebase functions accept the mobile HTTP contract',
  {skip:!host || !process.env.SPEEDAPP_FUNCTIONS_EMULATOR},async t=>{
    const base=process.env.SPEEDAPP_FUNCTIONS_EMULATOR
    assert.equal(new URL(base).hostname,'127.0.0.1')
    const app=initializeApp({projectId:'demo-speedapp'},'http-test')
    const db=getFirestore(app)
    t.after(async()=>{await db.terminate();await deleteApp(app)})
    const token='test-only-invitation'.repeat(2)
    await db.collection('coachInvites').doc(digest(token)).set({enabled:true,coachId:'http-test'})
    const post=(path,body,bearer)=>fetch(base+path,{method:'POST',headers:{
      'Content-Type':'application/json',...(bearer?{Authorization:'Bearer '+bearer}:{})},body:JSON.stringify(body)})
    const athlete={id:'b'.repeat(64),name:'HTTP fixture'}
    assert.equal((await post('/speedAppData/v1/summaries',{version:1,athlete})).status,401)
    const accepted=await post('/speedAppData/v1/summaries',{version:1,athlete},token)
    assert.equal(accepted.status,200)
    assert.deepEqual(await accepted.json(),{saved:true})
    assert.equal((await db.doc('coaches/http-test/athletes/'+athlete.id).get()).get('name'),athlete.name)
    assert.equal((await post('/speedAppProfile/v1/profile',{video:'unsupported'},token)).status,422)
  })
