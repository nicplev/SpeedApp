import { initializeApp } from 'firebase-admin/app'
import { getFirestore } from 'firebase-admin/firestore'
import { onRequest } from 'firebase-functions/v2/https'
import { generate } from './server.mjs'
import { pilotHandler } from './pilot.mjs'
import { pilotStore } from './store.mjs'

initializeApp()
const store = pilotStore(getFirestore())
const defaultModel = 'gpt-4.1-mini-2025-04-14'
const options = { region:'australia-southeast2', minInstances:0, maxInstances:2, concurrency:2,
  memory:'256MiB', timeoutSeconds:45, invoker:'public' }

export const speedAppData = onRequest({
  ...options, serviceAccount:'speedapp-data@speedapp-pilot-au.iam.gserviceaccount.com'
},pilotHandler('sync',store))
export const speedAppProfile = onRequest({
  ...options, serviceAccount:'speedapp-profile@speedapp-pilot-au.iam.gserviceaccount.com', secrets:['OPENAI_API_KEY']
},(req,res) => {
  const selected = process.env.OPENAI_MODEL || defaultModel
  return pilotHandler('profile',store,e => generate(e,{key:process.env.OPENAI_API_KEY,model:selected}),selected)(req,res)
})
