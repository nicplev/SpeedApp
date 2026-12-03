import { initializeApp } from 'firebase-admin/app'
import { getFirestore } from 'firebase-admin/firestore'
import { onRequest } from 'firebase-functions/v2/https'
import { defineSecret, defineString } from 'firebase-functions/params'
import { generate } from './server.mjs'
import { pilotHandler } from './pilot.mjs'
import { pilotStore } from './store.mjs'

initializeApp()
const store = pilotStore(getFirestore())
const key = defineSecret('OPENAI_API_KEY')
const model = defineString('OPENAI_MODEL',{default:'gpt-4.1-mini-2025-04-14'})
const options = { region:'australia-southeast2', minInstances:0, maxInstances:2, concurrency:2,
  memory:'256MiB', timeoutSeconds:45, invoker:'public' }

export const speedAppData = onRequest(options,pilotHandler('sync',store))
export const speedAppProfile = onRequest({...options,secrets:[key]},(req,res) => {
  const selected = model.value()
  return pilotHandler('profile',store,e => generate(e,{key:key.value(),model:selected}),selected)(req,res)
})
