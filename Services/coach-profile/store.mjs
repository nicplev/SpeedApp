import { FieldValue } from 'firebase-admin/firestore'

export function pilotStore(db, clock = Date.now) {
  const owner = id => db.collection('coaches').doc(id)
  const profile = (id,key) => owner(id).collection('profiles').doc(key)
  return {
    async coach(hash) {
      const invite = (await db.collection('coachInvites').doc(hash).get()).data()
      return invite?.enabled === true && typeof invite.coachId === 'string' &&
        /^[a-zA-Z0-9_-]{1,80}$/.test(invite.coachId) ? invite.coachId : null
    },
    async save(coach,{athlete,run}) {
      const batch = db.batch()
      const athleteRef = owner(coach).collection('athletes').doc(athlete.id)
      batch.set(athleteRef,{name:athlete.name,version:1,updatedAt:FieldValue.serverTimestamp()})
      if (run) batch.set(athleteRef.collection('runs').doc(run.id.toLowerCase()),{
        ...run,version:1,updatedAt:FieldValue.serverTimestamp()
      })
      await batch.commit()
    },
    async reserve(coach,id,ticket) {
      const now = clock()
      const day = new Date(now).toISOString().slice(0,10)
      const usage = owner(coach).collection('usage').doc(day)
      const entry = profile(coach,id)
      return db.runTransaction(async tx => {
        const [old, counter] = await tx.getAll(entry,usage)
        const data = old.data()
        if (data?.status === 'complete') return {draft:data.draft}
        if ((data?.status === 'pending' && data.until > now) || (counter.data()?.attempts ?? 0) >= 10) return {}
        tx.set(usage,{attempts:FieldValue.increment(1)},{merge:true})
        tx.set(entry,{status:'pending',ticket,until:now+90000})
        return {granted:true}
      })
    },
    async finish(coach,id,ticket,value) {
      const entry = profile(coach,id)
      await db.runTransaction(async tx => {
        if ((await tx.get(entry)).data()?.ticket !== ticket) throw Error('expired reservation')
        tx.set(entry,{...value,updatedAt:FieldValue.serverTimestamp()})
      })
    }
  }
}
